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

package App::IPBlockMgr::ASN;

$App::IPBlockMgr::ASN::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

#use App::IPBlockMgr::Util::IP;

use IO::File;
use Net::CIDR ':all';

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            # For access to parent properties/methods (like dbh)
            # MUST be present on init
            'main'      => undef,
            'verbose'   => 0,
            'debug'     => 0,
            }
            );

    return undef
        if ! $self->main;

    # And install command handled
    $self->main->add_command_handlers( $self,
        {
            ## AS Related commands
            #
            ## Load a new AS file, replace current contents
            ## should trigger revalidation of block/range/subnet entries
            'asnload'   => 'asnload',

            # Block a given AS
            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asnblock'  => 'asnblock',

            # given range should be blocked whilst in given AS
            'asnrange'  => 'asnrange',

            # given subnet should be blocked whilst in given AS
            'asnsubnet' => 'asnsubnet',
        } );

    return $self;
}

sub
ensure_db
{
    my $self = shift;
    my $dbh = shift;

    # Direct into supplied dbh
    # everything else must use object method

    $dbh->do( 'create table if not exists asn_batch(
        batch_id integer primary key autoincrement,
        load_dttm text not null,
        note text
        );' );

    $dbh->do( 'create table if not exists asn_info(
        asn integer primary key not null,
        batch integer not null default 0,
        country text not null,
        owner text no null,
        note text
        );' );
    $dbh->do( 'create unique index if not exists asninfo_asn_idx on asn_info( asn );' );

    $dbh->do( 'create table if not exists asn_range(
        batch integer not null default 0,
        lower_ip text not null,
        upper_ip text not null,
        asn integer not null
        );' );
    $dbh->do( 'create unique index if not exists asnrange_ips_idx on asn_range( lower_ip, upper_ip );' );
    $dbh->do( 'create index if not exists asnrange_lower_idx on asn_range( lower_ip );' );
    $dbh->do( 'create index if not exists asnrange_upper_idx on asn_range( upper_ip );' );
    $dbh->do( 'create index if not exists asnrange_asn_idx on asn_range( asn );' );

    # ASN blocks create their own named queues,
    # which should only be populated from these blocks
    $dbh->do( 'create table if not exists asn_block(
        asn integer not null,
        queue text not null,
        note text
        );' );
    $dbh->do( 'create unique index if not exists asn_block_idx on asn_block( asn, queue );' );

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
## Some elements are always in the parent

sub dbh         { my $self = shift; return $self->main->dbh(@_); }
sub filename    { my $self = shift; return $self->main->filename(@_); }
sub queue       { my $self = shift; return $self->main->queue(@_); }
sub asn         { my $self = shift; return $self->main->asn(@_); }
sub unblock     { my $self = shift; return $self->main->unblock(@_); }


#################################################################
#################################################################
##
##

sub
_get_bid
{
    my $self = shift;
    my $row = $self->dbh->selectrow_hashref( 'insert into asn_batch(note) values(?) returning *',
                    undef, 'loading '. shift || '' );
    print STDERR "Allocating batch id ". $row->{'id'}. "\n";
    return $row->{'id'};
}

sub
_remove_old_bid
{
    my $self = shift;
    my $bid = shift;

    # delete all old batch
    $self->dbh->do( 'delete from asnraw where batch != ?', $bid );
}

sub
_remove_old_asn
{
    my $self = shift;
    my $bid = shift;

    # delete all old asn
    $self->dbh->do( 'delete from asn_info where batch != ?', $bid );
}

sub
_ranges_for_asn
{
    my $self  = shift;
    my $asn   = shift;
    my $ranges = $self->dbh->selectall_arrayref( "select * from asn_range where asn = ?", { Slice => {} }, $asn );
    return $ranges;
}

sub
_blocks_for_asn
{
    my $self = shift;
    my $asn   = shift;
    my $blocks = $self->dbh->selectall_arrayref( "select * from asn_block where asn = ?", { Slice => {} }, $asn );
    return $blocks;
}

sub
_select_all_asn_not_updated
{
    my $self = shift;
    my $retiring = shift;

    # after loading a batch we need to deal with all dead asn
    my $rv = $self->dbh->selectall_hashref( 'select * from asn_info where batch != ?',
                                            'asn', undef, $retiring );

    return $rv;
}

sub
select_all_asn
{
    my $self = shift;

    my $rv = $self->dbh->selectall_hashref( 'select * from asn_info', 'asn' );

    return $rv;
}

sub
upsert_asn_range
{
    my $self = shift;
    my $bid = shift;
    my $lower_ip = shift;
    my $upper_ip = shift;
    my $asn = shift;

    my $rv = $self->dbh->selectrow_hashref( "insert into asn_range(batch,lower_ip,upper_ip,asn) values(?,?,?,?)
            on conflict( lower_up, upper_ip ) do update set batch = excluded.batch, asn = excluded.asn
            returning *",
            undef, $bid, $lower_ip, $upper_ip, $asn );

    return $rv;
}

sub
add_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    my $row = $self->dbh->selectrow_hashref(
                    'insert into asn_info( batch, asn, country, owner, note )
                        values(?,?,?,?,?) returning *',
                    undef, $batch, $asn, $cc, $desc, $note || '' );

    $hash->{$asn} = $row
        if $hash && $row;

    return;
}

sub
know_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    if ( exists $hash->{$asn} )
    {
        if ( $hash->{$asn}->{'batch'} != $batch )
        {
            $self->dbh->do( 'update asn_info set batch = ? where asn = ?', $batch, $asn );
            $hash->{$asn}->{'batch'} = $batch;
        }
    }
    else
    {
        $self->add_asn( $hash, $batch, $asn, $cc, $desc, $note );
    }
}


sub
generate_all_asn_block_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $blocks = $self->_blocks_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );

        foreach $block( @$blocks )
        {
            $queue = $block->{'queue'};

            # to ensure we don't wipe out previous work
            # flush each queue the first block we meet
            $flushed->{$queue} = $self->main->_flush_all_ip_for_queue( $queue )
                if ! exists $flushed->{$queue};

            # add all the queue entries for these ranges
            foreach my $range( @$ranges )
            {
                # Now get cidr set
                foreach $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
                {
                    $self->main->_add_ip( $cidr, $queue );
                }
            }
        }
    }
}

sub
_fetch_all_asn_block_queue
{
    my $self = shift;
    my $rv = $self->dbh->selectall_arrayref( "select distinct(queue) from asn_block order by queue",
                                              { Slice => {} }, undef);
    return $rv;
}

sub
flush_all_asn_block_queue
{
    my $self = shift;

    my $blkq = $self->_fetch_all_asn_block_queue(@_);

    foreach( @$blkq )
    {
        $self->main->_flush_all_ip_for_queue( $_->{'queue'} );
    }
    return;
}

sub
_add_asn_block_ip_entries
{
    my $self = shift;
    my $asn = shift;
    my $queue = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # add all the queue entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        foreach my $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
        {
            $self->main->_add_ip( $cidr, $queue );
        }
    }
    return;
}

sub
regenerate_all_asn_block_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $self->flush_all_asn_block_queue;
    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $blocks = $self->_blocks_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );

        foreach $block( @$blocks )
        {
            $self->_add_asn_block_ip_entries( $asn, $block->{'queue'}, $ranges );
        }
    }
}

sub
apply_all_asn_queue
{
    my $self = shift;

    my $blkq = $self->_fetch_all_asn_block_queue;

    ## And now we can signal to reapply all those queues
    foreach( @$blkq )
    {
        $self->main->_apply_these_queues( $_->{'queue'} );
    }
}


## bulkload an ASN file.
## format of file is assumed to be a tab-sep
## 
## * lower_ip
## * upper_ip
## * AS
## * country code
## * description

sub
asnload
{
    my $self = shift;

    my ( $file,$fh, $bid,$line,$allasn,$allasnblock,
        $retired, $row, $lower,$upper,$asn,$cc,$desc);

    $file = $self->filename;

    if ( ! -f $file )
    {
        # huh ?
        print STDERR "File $file does not exist\n";
        return undef;
    }
    if ( ! ( $fh = IO::File->new( $file ) ) )
    {
        print STDERR "Unable to open file $file\n";
        return undef;
    }

    $bid = $self->_get_bid( $file );

    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn

    while( defined ( $line = $fh->getline ) )
    {
        chomp $line;
        ($lower,$upper,$asn,$cc,$desc) = split /\t/, $line;

        # Filter out rfc1918 addresses
#                if ( ip_is_private( $lower )
#                   )
#               {
#                   # What about if the upper isn't?
#                   # or the upper is and the lower isn't ?
#                   print "Skipping $line\n"
#                       if $self->verbose;
#                   next;
#               }

        # ensure we know about this asn this load
        $self->know_asn( $allasn, $bid, $asn, $cc, $desc, '' );

        $row = $self->upsert_asn_range( $bid, $lopwer, $upper, $asn );

    }
    $fh->close;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go
    #
    $retired = $self->_select_all_asn_not_updated( $bid );
    foreach $asn( keys %$retired )
    {
        $self->_remove_asn( $asn );
    }

    # And now for simplicity we regenerate everything
    $self->regenerate_all_asn_block_queue;

    # and reapply ???
    $self->apply_all_asn_queue
        if $self->apply;

    return;
}

sub
_remove_asn
{
    my $self  = shift;
    my $asn   = shift;

    my $blocks = $self->_blocks_for_asn( $asn );
    my $ranges = $self->_ranges_for_asn( $asn );

    foreach my $block( @$blocks )
    {
        # removes ip_entries and asn_block entry
        $self->_unblockasnqueue( $asn, $block->{'queue'}, 1, $ranges );
    }

    # and finally remove the asn_info
    $self->dbh->do( 'delete from asn_info where asn = ?', $asn );

    return;
}

sub
_unblockasnqueue
{
    my $self   = shift;
    my $asn    = shift;
    my $queue  = shift;
    my $delete = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # Remove all the queue entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        foreach my $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
        {
            $self->main->_del_ip( $cidr, $queue );
        }
    }
    # and remove the block
    $self->dbh->do( 'delete from asn_block where asn = ? and queue = ?', $asn, $queue )
        if $delete;

    return;
}

sub
_asnblock
{
    my $self  = shift;
    my $asn   = shift;
    my $queue = shift;
    my $note  = shift || '';

    my ($asninfo,$asnblock);

    # verify asn
    #
    $asninfo = $self->_fetch_asn( $asn );

    if (!$asninfo)
    {
        die "No asn $asn found\n";
    }

    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_block( $asn, $queue );

    if ($asnblock)
    {
        print STDERR "asn block $asn/$queue already exists\n";
        return;
    }

    $asnblock = $self->dbh->selectrow_hashref( 'insert into asn_block(asn,queue,note) values(?,?,?) returning *',
                    undef, $asn, $queue, $note );

    # create asn_block entry 
    $self->_add_asn_block_ip_entries( $asn, $asnblock->{'queue'} );

    $self->main->_apply_these_queues( $asnblock->{'queue'} )
        if $self->apply;

    
}

sub
_asnunblock
{
    my $self  = shift;
    my $asn   = shift;
    my $queue = shift;

    # verify asn

    # create internal queue if not exists

    # create asn_block entry

    # 
_unblockasnqueue

    
}


sub
asnblock
{
    my $self = shift;

    # we require an asn and a queue name

    return $self->unblock
        ? $self->_asnunblock( $self->asn, $self->queue )
        : $self->_asnblock( $self->asn, $self->queue );
}


#################################################################
#################################################################
##
##

sub
asn_list
{
    my $self = shift;
    my $blocks = $self->ipt->fetch_current_asnblocks( 1 );
    map { printf "%-8s %s (%s)\n", $_->{'asn'}, $_->{'owner'}, $_->{'country'}; } @$blocks;
#    print Dumper( $blocks );
}

sub
asn_load
{
    my $self = shift;

    my ($bid,$file,$fh,@bits,$raws,$raw,@cidrs,@new,$row, $blocks,$lower,$line );

    $blocks = $self->ipt->fetch_current_asnblocks_as_hash( );

    foreach $file( @_ )
    {
        if ( ! -f $file )
        {
            # huh ?
            print STDERR "File $file does not exist\n";
            next;
        }
        else
        {
            # read_asn_detail
            #$asnset = read_asn_detail( $file );

            if ( $fh = IO::File->new( $file ) )
            {
                $bid = get_bid( $self, $file )
                    if ! $bid;
                while( $line = <$fh> )
                {
                    chomp $line;
                    @bits = split /\t/, $line;
                    $lower = $bits[0];

                    # test cheat, skip non-blocked
                    #next if ! exists $blocks->{$bits[2]};

                    # Filter out rfc1918 addresses
                    if ( ip_is_private( $lower )
                       )
                    {
                        # What about if the upper isn't?
                        # or the upper is and the lower isn't ?
                        print "Skipping $line\n"
                            if $self->verbose;
                        next;
                    }


                    $row = $self->upsert_asn_raw( $self->dbh, $bid, \@bits );

                    foreach my $dbh ( $self->handles )
                    {
                        $self->upsert_asn_raw( $dbh, $bid, \@bits );
                    }

                    # Always push matching entries for add incase ownership changed.
                    push @new, $row
                        if $row->{'id'} && exists $blocks->{$row->{'asn'}};

                }
            }
        }
    }
    # Now handle post-load
    if ($bid)
    {
        $raws = $self->dbh->fetch_rows( 'select * from asnraw where batch < ? and asn in (select asn from asnblock)', $bid );

        $self->retire_asn_blocks( $raws );

        # delete all old batch
        $self->remove_old_bid( $bid, $self->dbh, $self->handles );

        # And add any new batch that correspond to existing blocks
        $self->add_asn_blocks( \@new );


    }
    return $bid;
}

sub
__get_lines
{
    my $fh = shift;
    my $cnt = shift;
    my ($lines,$line);
    while( $cnt-- && ! $fh->eof && ($line = $fh->getline) )
    {
        $lines .= $line;
    };
    return $lines;
}

sub
fetch_current_asnblocks
{
    my $self = shift;
    my $detail = shift;
    my ($rows);

    if ($detail)
    {
        $rows = $self->dbh->fetch_rows(
            'select distinct(b.id),b.asn,b.severity,b.fresh,i.owner,i.country
            from asnblock b left join asnraw i on b.asn = i.asn order by asn' );
    }
    else
    {
        $rows = $self->dbh->fetch_rows( 'select * from asnblock' );
    }

    return $rows;
}
sub
asn_show
{
    my $self = shift;
    foreach my $ip( @_ )
    {
        print STDERR "Lookup ASN $ip\n";
        my $rows = $self->dbh->fetch_rows( 'select * from asnraw where asn = ?', $ip );
        print Dumper( $rows );
    }
}

sub
asn_lookup
{
    my $self = shift;
    foreach my $ip( @_ )
    {
        print STDERR "Lookup $ip\n";
        #my $rows = $self->dbh->fetch_rows( 'select * from asnraw where lower_ip <= ? and upper_ip >= ? and asn != 0', $ip, $ip );
        my $rows = $self->dbh->fetch_rows( 'select * from asnraw where lower_ip <= ? and upper_ip >= ?', $ip, $ip );
        print Dumper( $rows );
    }
}

sub
asn_bulkload
{
    my $self = shift;

    my ($bid,$file,$fh,@bits,$raws,$raw,@cidrs,@new,$row, $blocks,$lower,$line,$lines,$cnt,$junk,$result );

    $blocks = $self->ipt->fetch_current_asnblocks_as_hash( );

    foreach $file( @_ )
    {
        if ( ! -f $file )
        {
            # huh ?
            print STDERR "File $file does not exist\n";
            next;
        }
        else
        {

            if ( $fh = IO::File->new( $file ) )
            {
                $bid = $self->get_bid( $file )
                    if ! $bid;

                while( ! $fh->eof )
                {
                    $lines = '';
                    $cnt = 1000;

                    while( $cnt-- && ! $fh->eof && ($line = $fh->getline) )
                    {
                        ($lower,$junk) = split /\t/, $line, 2;
                        if ( ip_is_private( $lower ) )
                        {
                            # What about if the upper isn't?
                            # or the upper is and the lower isn't ?
                            print "Skipping $line\n"
                                if $self->verbose;
                        }
                        else
                        {
                            $lines .= $line;
                        }
                    };

                    if ( length( $lines ) )
                    {

                        $row = $self->dbh->fetch_row(
                                'select * from public.upsert_asnraw_bulk( ?, ? )', $bid, $lines );
                        # we only need the decoded json
                        print $self->dbh->show_err();
                        #print Dumper( $row );
                        $result = decode_json( $row->{'upsert_asnraw_bulk'} );
                        # and explicitly kill the row
                        $row = undef;

                        foreach my $dbh ( $self->handles )
                        {
                            $dbh->fetch_row( 'select * from public.upsert_asnraw_bulk( ?, ? )', $bid, $lines );
                        }

                        # save each row that matches a blocked asn
                        # TODO: There is a logical hole in this blocking refresh
                        # an individual entry could change ownership from a blocked ASN
                        # to an unblocked one.
                        # In this case we would not spot this as matching and would
                        # leave the old expanded blocking idc in place.
                        # This probably needs to be handled by removing this accumulation
                        # logic (and the lower section) and adding an asn block resync
                        # command
                        foreach $row( @{$result->{'rows'}} )
                        {
                            # Always push matching entries for add incase ownership changed.
                            push @new, $row
                                if exists $blocks->{$row->{'asn'}};
                        }
                    }

                }
            }
        }
    }
    # Now handle post-load
    if ($bid)
    {
        $raws = $self->dbh->fetch_rows( 'select * from asnraw where batch < ? and asn in (select asn from asnblock)', $bid );

        $self->retire_asn_blocks( $raws );

        # delete all old batch
        $self->remove_old_bid( $bid, $self->dbh, $self->handles );

        # And add any new batch that correspond to existing blocks
        $self->add_asn_blocks( \@new );


    }
    return $bid;
}


sub
add_asn_blocks
{
    my $self = shift;
    my $raws = shift;

    my ($raw,@cidrs,$cidr,$ipl,$new,$range,$message,$mask);

    # These entries want to be added to iptlive, but we need to convert them to cidr

    foreach $raw( @$raws )
    {
        $range = $raw->{'lower_ip'}. '-'. $raw->{'upper_ip'};
        $message = 'ASN '. $raw->{'asn'}. ', range '. $range;
        print $message, "\n"
            if $self->verbose;
        @cidrs = Net::CIDR::range2cidr( $range );
        foreach $cidr( @cidrs )
        {
            print "  $cidr\n"
                if $self->verbose;
            # add an iptlive, check for existing
            $new = undef;
            if ( $ipl = $self->ipt->fetch_live_matching_ip( $cidr ) )
            {
                # exists, so ensure we have it marked as an ASN block with suitable
                # long-term local expiry

                if ($ipl->{'srctype'} != 2)
                {
                    # subvert
                    $new = $self->new_asn_iptlive( $ipl, {
                        'message' => $message,
                        'fresh' => 1,
                        } );
                    print STDERR Dumper( $new )
                        if $self->debug;

                    $self->ipt->upsert_iptlive( $new );
                }
            }
            else
            {
                $mask = $cidr;
                $mask =~ s/.*\///;
                $new = $self->new_asn_iptlive( {
                    'ip'        => $cidr,
                    'mask'      => $mask,
                    'message'   => $message,
                    } );

                print STDERR Dumper( $new )
                    if $self->debug;
                $mask = $self->ipt->upsert_iptlive( $new );
                #print STDERR Dumper( $mask ), $self->iptdbh->errstr,"\n";

            }
        }
        #last;
    }
}

sub
new_asn_iptlive
{
    my $self = shift;
    return $self->ipt->new_iptlive_for_asn( @_ );
}

sub
retire_asn_blocks
{
    my $self = shift;
    my $raws = shift;

    my ($raw,@cidrs,$cidr,$ipl);

    # These entries want to be deleted from iptlive, but we need to convert them to cidr

    foreach $raw( @$raws )
    {
        @cidrs = Net::CIDR::range2cidr( $raw->{'lower_ip'}. '-'. $raw->{'upper_ip'} );
        foreach $cidr( @cidrs )
        {
            # Retire the iptlive,
            if ( $ipl = $self->ipt->fetch_live_matching_net( $cidr ) )
            {
                $self->ipt->delete_iptlive( $ipl );
                # then retire any idc
                #$self->retire_idc( $cidr );
                $self->retire_idc( $ipl->{'net'} );
            }
            else
            {
                print STDERR "Cannot retire ASN $raw->{'asn'} CIDR $cidr - iptlive not present\n";
            }
        }
    }
}

sub
asn_retire
{
    my $self = shift;
    my @block = @_;

    my ($asn,$blocks,$rows,$asnname);

    foreach $asn( @block )
    {
        if ( $asn !~ m/^\d+$/ )
        {
            print STDERR "Value $asn is not numeric\n";
            next;
        }
        # Ok, so get the list of ranges associted with this bunny
        $rows = $self->ipt->fetch_asnraws_for_asn( $asn );

        $rows = $self->dbh->fetch_rows( 'select * from iptlive where message like ?', 'ASN '. $asn. '%' );

        print "Got ", scalar(@$rows), " rows to retire\n";

        $self->dbh->db_execute( 'delete from asnblock where asn = ?', $asn );

        foreach( @$rows )
        {
            $self->retire_idc( $_->{'net'} );
            $self->dbh->db_execute( 'delete from iptlive where id = ?', $_->{'id'} );

        }

    } 
}

sub
asn_cleanup
{
    my $self = shift;

    my ($asndata,$asn,$blocks,$rows,$asnname);
    $blocks = $self->ipt->fetch_current_asnblocks( 1 );

    foreach $asndata( @$blocks )
    {
        $asn = $asndata->{'asn'};
        #print Dumper($asn);
        if ( $asn !~ m/^\d+$/ )
        {
            print STDERR "Value $asn is not numeric\n";
            next;
        }

        # Ok, so get the list of ranges associted with this bunny
        $rows = $self->ipt->fetch_asnraws_for_asn( $asn );

        if ( ! scalar @$rows )
        {
            print STDERR "ASN $asn has no associated IP blocks - remove any current blocks\n";

            $rows = $self->dbh->fetch_rows( 'select * from iptlive where message like ?', 'ASN '. $asn. '%' );

            print "Got ", scalar(@$rows), " rows to retire\n";

            # delete first so retirement code does not re-trigger
            $self->dbh->db_execute( 'delete from asnblock where asn = ?', $asn );

            foreach( @$rows )
            {
                $self->retire_idc( $_->{'net'} );
                $self->dbh->db_execute( 'delete from iptlive where id = ?', $_->{'id'} );
            }

        }

    }
}

sub
retire_idc
{
    my $self = shift;
    foreach my $ipt( @_ )
    {
        foreach my $dbh ( $self->handles )
        {
            $dbh->db_execute(
                'delete from ip_domain_ctrl
                    where lookup_type in (29,30,35)
                      and ip = ?',
                $ipt );
        }
    }
}

sub
asn_block
{
    my $self = shift;
    my @block = @_;

    my ($asn,$blocks,$rows);

    $blocks = $self->ipt->fetch_current_asnblocks_as_hash( );

    @block = keys %$blocks
        if scalar(@block) == 0 && $self->all;

    foreach $asn( @block )
    {
        if ( $asn !~ m/^\d+$/ )
        {
            print STDERR "Value $asn is not numeric\n";
            next;
        }
        if ( ! $self->force && exists $blocks->{$asn} )
        {
            print STDERR "ASN $asn is already blocked (and -f not supplied)\n";
            next;
        }
        if ( ! exists $blocks->{$asn} )
        {
            $self->dbh->db_execute( 'insert into asnblock(asn,severity) values(?,1)', $asn );
            $blocks = $self->ipt->fetch_current_asnblocks_as_hash( );
        }

        # Ok, so get the list of ranges associted with this bunny
        $rows = $self->ipt->fetch_asnraws_for_asn( $asn );

        $self->add_asn_blocks( $rows );
    }
}

sub
ip_is_private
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
asn_detail
{
    my $self = shift;
    my $asnset = read_asn_detail( shift );
}

sub
read_asn_detail
{
    my $file = shift;
    # We do a pass over the input file to build the current set of ASN/name/country keyed by ASN

    my ($asnset, $fh, $line, @bits, );

    if ( $fh = IO::File->new( $file ) )
    {
        $asnset = {};
        while( $line = <$fh> )
        {
            chomp $line;
            @bits = split /\t/, $line;
            $asnset->{$bits[2]} = {
                'asn' => $bits[2],
                'c'   => $bits[3],
                'n'   => $bits[4],
                }
                if ! exists $asnset->{$bits[2]};
        }
        $fh->close;
        print Dumper($asnset);
    }
    return $asnset;
}

sub
load_asn_detail
{
    my $self = shift;
    my $bid = shift;
    my $detail = shift;

    my ($d,$row,$raws);

    foreach $d ( values %$detail )
    {
        # Attempt update
        if ( ! ( $row = $self->dbh->fetch_row(
            'update asndetail set batch = ?, country = ?, owner = ?
                        where asn = ?
                        returning *',
                    $bid, $d->{'c'}, $d->{'n'}, $d->{'asn'} ) ) )
        {
            # update failed, do insert
            $row = $self->dbh->fetch_row(
                'insert into asndetail( batch, asn, country, owner )
                    values(?,?,?,?)
                    returning *',
                $bid, $d->{'asn'}, $d->{'c'}, $d->{'n'} );
        }
    }

    # Now handle post-load
    if ($bid)
    {
        $raws = $self->dbh->fetch_rows( 'select * from asndetail where batch < ?' );

        map { $self->asn_retire( $_->{'asn'} ) } @$raws;

        # delete all old batch
        $self->dbh->db_execute( 'delete from asndetail where batch < ?', $bid );

    }

}

1;

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
