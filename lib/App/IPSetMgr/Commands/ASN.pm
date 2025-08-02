#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for ASN specifics
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::ASN;

$App::IPSetMgr::Commands::ASN::VERSION = '1.0';

use App::IPSetMgr::Commands::base_fileload;
use base qw(App::IPSetMgr::Commands::base_fileload);

use File::Basename;

use Net::IP;
use Net::CIDR ':all';

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            # We maintain our own distinct DB as maintainance
            # can cause the file lock to be held for a long time
            # It will only be the smaller number of actioned asn
            # entries that will cause transfers into the main db
            'asndbh'    => undef,
            'dbhfname'  => undef,

            '_asn'      => undef,
            '_asnstr'   => undef,

            '_bid'      => undef,
            '_loadcnt'  => undef,
            '_known'    => undef,

            }
            );

    $self->main->AddOptions( {
            'asndatabase=s'     => undef,

            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asn=s'             => undef,

        } );


    # And install command handlers
    $self->main->add_command_handlers( $self,
        {
            ## AS Related commands
            #
            ## Load a new AS file, replace current contents
            ## should trigger revalidation of block/range/subnet entries
            'asnload'   => 'asnload',

            'asncleanup'=> 'asncleanup',
            'asnbuild'  => 'asnbuild',

            # add/remove a given AS
            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asnsetentry'       => 'asnsetentry',

            # Simple shortcuts
            'asnblock'  => 'asnblock',
            'asnunblock'=> 'asnunblock',

            'asnsetlist'        => 'asnsetlist',


            # given range should be included whilst in given AS
            'asnrange'  => 'asnrange',

            # given subnet should be included whilst in given AS
            'asnsubnet' => 'asnsubnet',
        } );

    return $self;
}

#################################################################
#################################################################


#################################################################
#################################################################

sub
preflight_check
{
    my $self = shift;

    # No need to SUPER

    my $asn = $self->main->asn;

    if ( defined $asn )
    {
        ## something supplied, validate and cook into local version
        #
        if ( ( $asn !~ m/^(asn?)?(\d+)/i ) )
        {
            $self->fail( "ASN must be supplied as AS12345 or 12345\n" );
        }
        $self->_asn( $2 );
        $self->_asnstr( 'AS'.$2 );
    }
    $self->ensure_db;
}

sub
ensure_db
{
    my $self = shift;

    my ($dbh,$file);

    # we need a filename to open
    $file = $self->main->asndatabase;

    # We will assume the primary has done the complaining about existence and init
    $file = dirname($self->main->database) . '/asn.db'
        if ! $file;

    $self->dbhfname( $file );

    $dbh = DBI->connect( 'dbi:SQLite:dbname='.  $file,
                            '', '',
                        { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                        );

    $self->asndbh( $dbh );

    # Direct into supplied dbh
    # everything else must use object method

    # https://sqlite.org/lang_createtable.html
    # If an INSERT statement attempts to insert a NULL value
    # into a rowid or integer primary key column, the system
    # chooses an integer value to use as the rowid automatically.
    $dbh->do( 'create table if not exists asn_batch(
        batch_id integer primary key not null,
        load_dttm text not null,
        count integer default 0,
        note text
        );' );
    $self->db_warn;

    $dbh->do( 'create table if not exists asn_info(
        asn integer primary key not null,
        batch_id integer not null default 0,
        country text not null,
        owner text no null,
        note text
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asninfo_asn_idx on asn_info( asn );' );
    $self->db_warn;

    $dbh->do( 'create table if not exists asn_range(
        batch_id integer not null default 0,
        lower_ip text not null,
        upper_ip text not null,
        asn integer not null
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asnrange_ips_idx on asn_range( lower_ip, upper_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_lower_idx on asn_range( lower_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_upper_idx on asn_range( upper_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_asn_idx on asn_range( asn );' );
    $self->db_warn;

    # ASN blocks create their own named sets,
    # which should only be populated from these blocks
    $dbh->do( 'create table if not exists asn_set_entry(
        asn integer not null,
        setname text not null,
        note text
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asn_set_entry_idx on asn_set_entry( asn, setname );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asn_setname_idx on asn_set_entry( setname );' );
    $self->db_warn;

    # TODO: define tables to allow blocking of
    #
    #  * a given range block of an asn
    #    addition requires the asn range exists or the subnet is in the asn
    #    removal occurs when the range changes
    #       investigate shrinkage when lower_ip or upper_ip entry
    #       is still part of the same asn, or just kill
    #
    #  * a given subnet of an asn
    #    addition requires the subnet is in the asn
    #    removal occurs when the subnet is no longer owned by the asn

    return 1;
}

#################################################################
#################################################################
##
##

sub
db_warn
{
    my $self = shift;
    print STDERR "ASNDB: ", ($_[0] || ''), $self->asndbh->errstr, "\n"
        if $self->asndbh->errstr;
}

sub
__AS_str
{
    my $asn = shift;
    return 'AS'. $asn;
}

sub
_allocate_bid
{
    my $self = shift;

    my ($row,$time);

    $time = time;

    # Use the sqlite auto-fill mech (trigged by null insert on primary key)
    # to ensure we have a batch_id
    $self->asndbh->do( 'insert into asn_batch(batch_id,load_dttm,count,note) values(?,?,?,?)',
                    undef, undef, $time, 0, 'loading '. shift || '' );
    $self->db_warn;

    $row = $self->asndbh->sqlite_last_insert_rowid();
    $self->db_warn;

    $row = $self->asndbh->selectrow_hashref( 'select * from asn_batch where batch_id = ?',
                    undef, $row );
    $self->db_warn;

    print STDERR "Allocating batch id ". $row->{'batch_id'}. "\n";
    return $row->{'batch_id'};
}

sub
_update_bid
{
    my $self = shift;
    my $bid = shift;
    my $count = shift;
    $self->asndbh->do( 'update asn_batch set count = ? where batch_id = ?',
                    undef, $count, $bid );
    $self->db_warn;

    return 1;
}

sub
_fetch_last_good_bid
{
    my $self = shift;
    my ($row);
    $row = $self->asndbh->selectrow_hashref( 'select * from asn_batch where count > 0 order by load_dttm desc limit 1', undef );
    $self->db_warn;
    return $row->{'batch_id'};
}

sub
_remove_old_bid
{
    my $self = shift;
    my $bid = shift;

    # delete all old batch
    $self->asndbh->do( 'delete from asn_batch where batch_id != ?', undef, $bid );
    $self->db_warn;
}

sub
_remove_old_asn
{
    my $self = shift;
    my $bid = shift;

    # delete all old asn
    $self->asndbh->do( 'delete from asn_info where batch_id != ?', undef, $bid );
    $self->db_warn;
}

sub
_fetch_asn
{
    my $self = shift;
    my $asn = shift;
    my $rv = $self->asndbh->selectrow_hashref( "select * from asn_info where asn = ?",
                                              { Slice => {} }, $asn
                                          );
    $self->db_warn;
    return $rv;
}



sub
_ranges_for_asn
{
    my $self  = shift;
    my $asn   = shift;
    my $ranges = $self->asndbh->selectall_arrayref( "select * from asn_range where asn = ?", { Slice => {} }, $asn );
    $self->db_warn;
    return $ranges;
}

sub
_fetch_asn_set_entry_for_set
{
    my $self = shift;
    my $asn  = shift;
    my $setname = shift;
    my $asn_set_entry = $self->asndbh->selectrow_hashref( "select * from asn_set_entry where asn = ? and setname = ?",
                        { Slice => {} }, $asn, $setname );
    $self->db_warn;
    return $asn_set_entry;
}

sub
_set_entries_for_asn
{
    my $self = shift;
    my $asn   = shift;
    my $blocks = $self->asndbh->selectall_arrayref( "select * from asn_set_entry where asn = ?", { Slice => {} }, $asn );
    $self->db_warn;
    return $blocks;
}

sub
_select_all_asn_not_updated
{
    my $self = shift;
    my $retiring = shift;

    # after loading a batch we need to deal with all dead asn
    my $rv = $self->asndbh->selectall_hashref( 'select * from asn_info where batch_id != ?',
                                            'asn', undef, $retiring );
    $self->db_warn;

    return $rv;
}

sub
_select_all_asn
{
    my $self = shift;

    my $rv = $self->asndbh->selectall_hashref( 'select * from asn_info', 'asn' );
    $self->db_warn;

    return $rv;
}

sub
_remove_asn_set_entry
{
    my $self = shift;
    my $asn = shift;
    my $setname = shift;

    # and remove the block
    $self->asndbh->do( 'delete from asn_set_entry where asn = ? and setname = ?', undef, $asn, $setname );
    $self->db_warn;

    return;
}

sub
_upsert_asn_cidr
{
    my $self = shift;
    my $bid = shift;
    my $asn = shift;

    my ($cp,$ip,$rv);

    foreach $ip( @_ )
    {
        $cp = new Net::IP( $ip );
        if ( $cp )
        {
            $rv += $self->upsert_asn_range( $bid, $cp->ip, $cp->last_ip, $asn );
        }
        else
        {
            print STDERR "Cannot parse cidr $ip\n";
        }
    }
    return $rv;
}

sub
__new_ip_and_type
{
    my $ip = shift;
    my ($lip,$ltt,$lt);

    $lip = new Net::IP( $ip );
    $ltt = $lip->iptype();

    $lt = (($ltt ne 'PUBLIC') && ($ltt ne 'GLOBAL-UNICAST')) ? 1:0;

    return ($lip,$ltt,$lt);
}

sub
upsert_asn_range
{
    my $self = shift;
    my $bid = shift;
    my $lower_ip = shift;
    my $upper_ip = shift;
    my $asn = shift;

    my ($rv,$lt,$ut,$lip,$uip,$ltt,$utt);

    ## Current source mixes types to produce larger ranges
    ## To simplify we will use the following rules.
    ##
    ## * if the lower and upper are both PUBLIC we use this.
    ## * if neither the lower or upper are PUBLIC we ignore this
    ## * on a mixture of PUBLIC and something else we convert
    ##   to CIDRs and then evaluate each range by the same rules.
    ##
    ## Of course, IPV6 doesn't have anything as clean as PUBLIC
    ## but instead likes "GLOBAL-UNICAST', so we use a generator
    ## function to handle any checks to single source

    ($lip,$ltt,$lt) = __new_ip_and_type( $lower_ip );
    ($uip,$utt,$ut) = __new_ip_and_type( $upper_ip );

    if ( $lt || $ut )
    {
        # Some discrepancy, dig deeper

        if ( $lt && $ut )
        {
            print STDERR "Ignoring $lower_ip($ltt/$lt) - $upper_ip($utt/$ut)\n"
                if $self->verbose;
            return 0;
        }
        # No PUBLIC at all, quietly ignore
        return undef
            if $lt && $ut;

        # Mixture
        print STDERR "Investigating $lower_ip($ltt/$lt) - $upper_ip($utt/$ut)\n"
            if $self->verbose;

        my ($basecidr,$slip,$ulip,@l,$c,$cp);

        # so, a mix, so split and recurse
        @l = Net::CIDR::range2cidr( $lower_ip. '-'. $upper_ip );

        # But if there is only one, we have to manually split and recurse
        if ( scalar( @l ) < 2 )
        {
            # split the range by using a larger mask
            if ( ! ($basecidr = new Net::IP( $l[0] )) )
            {
                print STDERR "Could not cidr $l[0]\n";
                return undef;
            }

            $self->_upsert_asn_cidr( $bid, $asn,
                                $basecidr->ip. '/'. ( $basecidr->mask + 1 ),
                                $basecidr->last_ip. '/'. ( $basecidr->mask + 1 ) );
            print STDERR "Split range to larger mask\n"
                if $self->verbose;
        }
        else
        {
            # normal stuff
            $self->_upsert_asn_cidr( $bid, $asn, @l );
            print STDERR "Split range to cidr set\n"
                if $self->verbose;
        }
        return undef;
    }

    # cannot use returning clause as primary system only has v3.34 (needs to be v.3.35.0)
    #my $rv = $self->asndbh->selectrow_hashref( "insert into asn_range(batch,lower_ip,upper_ip,asn) values(?,?,?,?)
    #        on conflict( lower_up, upper_ip ) do update set batch = excluded.batch, asn = excluded.asn
    #        returning *",
    #        undef, $bid, $lower_ip, $upper_ip, $asn );

    #$self->asndbh->do( "insert into asn_range(batch_id,lower_ip,upper_ip,asn) values(?,?,?,?)
    #        on conflict( lower_ip, upper_ip ) do update set batch_id = excluded.batch_id, asn = excluded.asn",
    #        undef, $bid, $lower_ip, $upper_ip, $asn );
    #$self->db_warn;

    $rv = $self->asndbh->do( "insert into asn_range(batch_id,lower_ip,upper_ip,asn) values(?,?,?,?) on conflict do nothing",
                            undef, $bid, $lower_ip, $upper_ip, $asn );
    $self->db_warn;
    if ( ! $rv )
    {
        # No rows inserted, do an update
        $rv = $self->asndbh->do( "update asn_range set batch_id = ?, asn = ? where lower_ip = ? and upper_ip = ?",
                                undef, $bid, $asn, $lower_ip, $upper_ip );
        $self->db_warn;
    }

    return 1;
}

sub
add_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    #my $row = $self->asndbh->selectrow_hashref(
    #                'insert into asn_info( batch_id, asn, country, owner, note )
    #                    values(?,?,?,?,?) returning *',
    #                undef, $batch, $asn, $cc, $desc, $note || '' );
    $self->asndbh->do( 'insert into asn_info( batch_id, asn, country, owner, note ) values(?,?,?,?,?)',
                    undef, $batch, $asn, $cc, $desc, $note || '' );
    $self->db_warn;

    my $row = $self->asndbh->selectrow_hashref( 'select * from asn_info where asn = ?', undef, $asn );
    $self->db_warn;

    $hash->{$asn} = $row
        if $hash && $row;

    return;
}

sub
_sets_of_set_entries_for_asn
{
    my $self = shift;
    my $asn = shift;

    my ($set_entries,$set_entry,@sets,$setname,$set);

    $set_entries = $self->_set_entries_for_asn( $asn );

    foreach $set_entry( @$set_entries )
    {
        $setname = $set_entry->{'setname'};
        if ( ! ( $set = $self->require_valid_setname( $setname ) ) )
        {
            $self->print( "Skipping invalid set $setname for $asn" );
            next;
        }
        push @sets, $set;
    }
    return wantarray ? @sets : \@sets;
}


sub
_generate_all_asn_entry_set
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $set_entries, $set_entry, $ranges, $range, $setname, $set, $cidr, $source );

    # And now for simplicity we regenerate everything
    $allasn = $self->_select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $set_entries = $self->_sets_of_set_entries_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );
        $source = __AS_str( $asn );

        foreach $set( @$set_entries )
        {

            $set->flush_set_source( $source );

            # add all the set entries for these ranges
            foreach my $range( @$ranges )
            {
                $set->add_ip_entries( '', $source,
                         Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
            }
        }
    }
}

sub
_fetch_all_asn_entry_setnames
{
    my $self = shift;
    my ($rv,@setnames);

    $rv = $self->asndbh->selectall_arrayref( "select distinct(setname) from asn_set_entry order by setname",
                                              { Slice => {} } );
    $self->db_warn;
    @setnames = map { $_->{'setname'}; } @$rv;
    return wantarray ? @setnames : \@setnames;
}

sub
_add_asn_set_entry_ip_entries
{
    my $self = shift;
    my $asn = shift;
    my $set = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    my $source = __AS_str( $asn );

    # add all the set entries for these ranges
    foreach my $range( @$ranges )
    {
        $set->add_ip_entries( '', $source,
                 Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
    }
    return;
}

sub
_regenerate_all_asn_entry_set
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $set_entries, $set, $ranges, $range, $cidr, $source );

    $allasn = $self->_select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $set_entries = $self->_sets_of_set_entries_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );
        $source = __AS_str( $asn );

        foreach $set( @$set_entries )
        {
            $set->flush_set_source( $source );
            $self->_add_asn_set_entry_ip_entries( $asn, $set, $ranges );
        }
    }
}

sub
apply_all_asn_set
{
    my $self = shift;

    ## And now we can signal to reapply all those sets
    $self->main->apply_named_sets( $self->_fetch_all_asn_entry_setnames );
    return;
}

sub
__ip_is_private
{
    my $ip = shift;
    return (   $ip =~ m/^10\./
            or $ip =~ m/^172\.(1[6789]|2[0-9]|3[01])\./
            or $ip =~ m/^192\.168/
            or $ip =~ m/^169\.254/
            or $ip =~ m/^127\./
            or $ip =~ m/^::/
            or $ip =~ m/^fe[0-9a-f]0::/
            or $ip =~ m/^ff[0-9a-f][0-9a-f]::/
           );
}

sub
_show_asnblock
{
    my $self = shift;
    my $asnblock = shift;
    print join( ' ', $asnblock->{'asn'}, $asnblock->{'setname'}, $asnblock->{'note'} ),"\n";
    return;
}

sub
_show_asn_info
{
    my $self = shift;
    my $i = shift;
    print join( ' ', $i->{'asn'}, $i->{'country'}, $i->{'owner'}, $i->{'note'} ),"\n";
    return;
}

#################################################################
#################################################################

sub
_ensure_known_asn
{
    my $self = shift;

    my ( $asn, $cc, $desc, $note ) = @_;

    my $hash = $self->_known;
    my $batch = $self->_bid;

    if ( exists $hash->{$asn} )
    {
        if ( $hash->{$asn}->{'batch_id'} != $batch )
        {
            $self->asndbh->do( 'update asn_info set batch_id = ? where asn = ?', undef, $batch, $asn );
            $self->db_warn;
            $hash->{$asn}->{'batch_id'} = $batch;
        }
    }
    else
    {
        $self->add_asn( $hash, $batch, $asn, $cc, $desc, $note );
    }
}

sub
parse_line
{
    my $self = shift;
    my $line = shift;

    my ($lower,$upper,$asn,$cc,$desc) = split /\s+/, $line, 5;

    # ensure we know about this asn this load
    $self->_ensure_known_asn( $asn, $cc, $desc, '' );

    my $rv = $self->upsert_asn_range( $self->_bid, $lower, $upper, $asn, 0 );
    $self->_loadcnt( $self->_loadcnt + $rv );

    return $rv;
}


#################################################################
#################################################################
## bulkload an ASN file.
## format of file is assumed to be a tab-sep
##
## * lower_ip
## * upper_ip
## * AS
## * country code
## * description

sub
_asnfileload
{
    my $self = shift;

    $self->_bid( $self->_allocate_bid( $self->filename || ''  ) );
    $self->_loadcnt( 0 );
    $self->_known( $self->_select_all_asn );; # all known asn as hash keyed by asn

    $self->load( @_ );
    
    # and update the bid with the row count
    $self->_update_bid( $self->_bid, $self->_loadcnt );

    return $self->_loadcnt;
}


sub
asnload
{
    my $self = shift;

    $self->validate_params;

    $self->_asnfileload( @_ )
        || return undef;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go

    print STDERR "Old ASN cleanup - begins\n";
    $self->_asncleanup( $self->_bid );
    print STDERR "Old ASN cleanup - completes\n";

    # And now for simplicity we regenerate everything
    print STDERR "Regenerate all set entries for ASN entries - begins\n";
    $self->_regenerate_all_asn_entry_set;
    print STDERR "Regenerate all set entries for ASN entries - completes\n";

    # and reapply ???
    $self->apply_all_asn_set
        if $self->apply;

    return;
}

sub
_asncleanup
{
    my $self = shift;
    my $bid  = shift;

    my ($retired,$asn);

    print STDERR "_asncleanup: $bid\n"
        if $self->debug;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go
    #
    $retired = $self->_select_all_asn_not_updated( $bid );
    foreach $asn( keys %$retired )
    {
        $self->_remove_asn( $asn );
    }

}

sub
asncleanup
{
    my $self = shift;

    my $bid = $self->_fetch_last_good_bid;

    return $self->_asncleanup( $bid );
}

sub
asnbuild
{
    my $self = shift;

    # And now for simplicity we regenerate everything
    $self->_regenerate_all_asn_entry_set;

    # and reapply ???
    $self->apply_all_asn_set
        if $self->apply;
}

sub
_remove_asn
{
    my $self  = shift;
    my $asn   = shift;

    my $set_entries = $self->_sets_of_set_entries_for_asn( $asn );
    my $ranges = $self->_ranges_for_asn( $asn );

    foreach my $set( @$set_entries )
    {
        # removes ip_entries and asn_set_entry entry
        $self->_unblockasnset( $asn, $set, 1, $ranges );
    }

    # and finally remove the asn_info
    $self->asndbh->do( 'delete from asn_info where asn = ?', undef, $asn );
    $self->db_warn;

    return;
}

sub
_unblockasnset
{
    my $self   = shift;
    my $asn    = shift;
    my $set  = shift;
    my $delete = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # Remove all the set entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        $set->delete_ip_entries(
                 Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
    }
    # and remove the block
    $self->asndbh->do( 'delete from asn_set_entry where asn = ? and set = ?', undef, $asn, $set->{'setname'} )
        if $delete;
    $self->db_warn;

    return;
}

sub
_asnadd
{
    my $self  = shift;
    my $asninfo   = shift;
    my $setinfo = shift;
    my $note  = shift || '';

    my ($asnblock);

    $asnblock = $self->_fetch_asn_set_entry_for_set( $asninfo->{'asn'}, $setinfo->setname );

    if ($asnblock)
    {
        $self->fail( "asn entry for ". $asninfo->{'asn'}. '/'. $setinfo->setname. " already exists\n" );
    }

    # we don't return anything from this insert, so ...
    $asnblock = $self->asndbh->do( 'insert into asn_set_entry(asn,setname,note) values(?,?,?)',
                    undef, $asninfo->{'asn'}, $setinfo->setname, $note );
    $self->db_warn;

    if (!$asnblock)
    {
        $self->fail( "asn entry for ". $asninfo->{'asn'}. '/'. $setinfo->setname. " failed\n" );
    }

    $asnblock = $self->_fetch_asn_set_entry_for_set( $asninfo->{'asn'}, $setinfo->setname );
    $self->_show_asnblock( $asnblock );

    # create asn_set_entry row
    $self->_add_asn_set_entry_ip_entries( $asninfo->{'asn'}, $setinfo );

    $setinfo->apply
        if $self->apply;
}

sub
_asnremove
{
    my $self  = shift;
    my $asninfo   = shift;
    my $setinfo = shift;
    my $note  = shift || '';

    my ($asnblock);
    print STDERR "_asnremove: Entry\n";

    $asnblock = $self->_fetch_asn_set_entry_for_set( $asninfo->{'asn'}, $setinfo->setname );

    $self->fail( "No set entry for ". $asninfo->{'asn'}. '/'. $setinfo->setname. "\n" )
        if ! $asnblock;

    $asnblock = $self->_fetch_asn_set_entry_for_set( $asninfo->{'asn'}, $setinfo->setname );
    $self->_show_asnblock( $asnblock );

    # remove any ip_entries in the set for this asn
    $setinfo->flush_set_source( __AS_str( $asninfo->{'asn'} ) );

    # remove asn_set_entry rows
    $self->_remove_asn_set_entry( $asninfo->{'asn'}, $setinfo->setname );

    $setinfo->apply
        if $self->apply;


}

sub
_asnsetentry
{
    my $self = shift;
    my $set = shift;

    my ($asn, $asninfo, $rv);

    $rv = 1;

    foreach $asn( @_ )
    {
        # verify asn
        if ( ! ( $asninfo = $self->_fetch_asn( $asn ) ) )
        {
            $self->print( "No asn $asn found - skipping\n" )
            next;
        }

        $self->_show_asn_info( $asninfo );

        $rv &&= $self->remove
              ? $self->_asnremove( $asninfo, $set )
              : $self->_asnadd( $asninfo, $set );
    }
    return $rv;
}

sub
asnblock
{
    my $self = shift;
    $self->remove( 0 );
    return $self->asnsetentry( @_ );
}


sub
asnunblock
{
    my $self = shift;
    $self->remove( 1 );
    return $self->asnsetentry( @_ );
}


sub
asnsetentry
{
    my $self = shift;

    # we require an asn and a set name
    my ($asninfo,$set,$rv);

    $set = $self->require_valid_setname;

    $self->fail( "No ASN provided either as --asn XXXX or parameters\n" )
        if ! defined $self->_asn && ! scalar(@_);

    $rv = 1;

    $rv &&= $self->_asnsetentry( $set, $self->_asn )
        if defined $self->_asn;

    $rv &&= $self->_asnsetentry( $set, @_ )
        if scalar( @_ );

    return $rv;
}

sub
asnsetlist
{
    my $self = shift;

    # we require an asn and a set name
    my ($asninfo,$set,$rv);

    $set = $self->require_valid_setname;

    $self->fail( "No ASN provided either as --asn XXXX or parameters\n" )
        if ! defined $self->_asn && ! scalar(@_);

    $rv = 1;

    $rv &&= $self->_asnsetentry( $set, $self->_asn )
        if defined $self->_asn;

    $rv &&= $self->_asnsetentry( $set, @_ )
        if scalar( @_ );

    return $rv;
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Commands::ASN> - asn data and asn set management

=head1 SYNOPSIS

This module handles loading of ASN IP Range data and the
management of sets that contain range data for given ASN.

=head2 asnload

The asnload routine loads a given file which contains lines
containing the following fields separated by TAB characters

* Lower IP
* Upper IP
* ASN
* Country
* Owner Name

The data is loaded into two tables

* asn_info - a record for each distinct ASN
* asn_range - a record for each range with its ASN

Each time a file is loaded a batch_id is allocated and asn_info
and asn_range is inserted/updated with the current data and the
batch_id. This allows a post-load routines to handle purge/cleanup
of obsolete/removed items. These routines can be called
separately as asncleanup and asnbuild.

    ipsetmgr --command asnload --file ip2asn.tsv

=head2 asncleanup

Perform a prune of all non-current batch_id entries in asn_info
and asn_set_entry.

=head2 asnbuild

Flush and rebuild all sets referenced in asn_set_entry with the
current data from the asn_entry table.


=head2 asnsetentry (asnblock/asnunblock)

Converts all asn_range records for the supplied ASN into CIDR-based
items and adds them to the supplied Q.

Addition to a set,

    ipsetmgr --command asnsetentry --setname q_asn_block [--asn XXXX] [ XXX, ...]

    ipsetmgr --command asnblock    --setname q_asn_block [--asn XXXX] [ XXX, ...]

and removal

    ipsetmgr --command asnsetentry --setname q_asn_block --remove [--asn XXXX] [ XXX, ...]

    ipsetmgr --command asnunblock  --setname q_asn_block [--asn XXXX] [ XXX, ...]

At least one ASN must be supplied in all cases.


=head2 asnspecial

There are two special automatic asn/range functions that can be enabled/disabled.

The first is a set of ranges corresponding to private IP address which can be
used in a set. This is helpful as the current ASN data source places these ranges
in ASN 0, marked as "Not routed".  Whilst correctly configured border gateways
would use this information to ensure private space was not routed to the
outside world this status is not appropriate within the border. To avoid problems
there

    ipsetmgr --command asnq1918 --setname q_asn_xcpt_1918

The other special is to handle Private Use ASNs as defined in RFC1930 and RFC6996.
As with private IP space, these are specifically border control issues and normal
servers should not meet these ranges unless they are internal. However, these have
been seen to appear on live data feeds in non-rfc1918 space and it may well be
appropriate to ensure they can be acted on.


=head1 VERSION

version 2.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
