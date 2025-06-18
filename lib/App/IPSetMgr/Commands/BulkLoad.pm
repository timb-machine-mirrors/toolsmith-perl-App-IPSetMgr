#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for bulk loading ipset and iptables-extras files
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::BulkLoad;

$App::IPSetMgr::Commands::BulkLoad::VERSION = '1.0';

use App::IPSetMgr::Commands::base_fileload_for_set;
use base qw(App::IPSetMgr::Commands::base_fileload_for_set);

use App::IPSetMgr::Util::IP;

use IO::File;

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

    my $self = $class->SUPER::new( shift || {},
                @_,
            );

    return undef
        if ! $self;

    # And install command handler
    $self->main->add_command_handlers( $self,
        {
            'bulkload'  => 'bulkload',
        } );

    return $self;
}

#################################################################
#################################################################


sub
parse_line
{
    my $self = shift;
    my $line = shift;

    my (@b,$ip,$l,$comment);

    @b = split /\s+/, $line;

    # ipset save
    return undef if $b[0] eq 'create';

    # ipset save
    if ( $b[0] eq 'add' )
    {
        # queuename followed by IP
        # $b[2] = IP.
        shift @b;
        shift @b;
    }
    else
    {
        # assume ipt which is basically the same verb & queue 
    }

    if ( ! ( $l = App::IPSetMgr::Util::IP->new( $b[0] ) ) )
    {
        print STDERR "Ignoring <$b[0]> ". $App::IPSetMgr::Util::IP::Error. "\n";
        return undef;
    }
    shift @b;
    if ( $b[0] eq 'comment' )
    {
        # comment present, ought to cut from original line but pah!
        shift @b;
        $comment = join( ' ', @b );
    }
    else
    {
        $comment = '';
    }
    # TODO: strip quotes from comment
    
    return ($l,$comment);
}

sub
validate_params
{
    my $self = shift;

    $self->die( "format must be ipset or ipt" )
        if $self->format ne 'ipset' && $self->format ne 'ipt';
        
    return $self->SUPER::validate_params;
}

sub
bulkload
{
    my $self = shift;

    $self->validate_params;
        
    return $self->load( @_ );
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

B<App::IPSetMgr::Commands::BulkLoad> - Bulk load queue data

=head1 SYNOPSIS

This module handles loading of IP data.

=head2 bulkload

The bulkload routine loads a given file which contains lines
containing either plain IP/cidr or ipset save data.

=head1 VERSION

version 1.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
